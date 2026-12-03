@testable import LampBoardCore
import Foundation
import TestKit

/// The teams (§4.7, §9): the folder format and its validator, the five example
/// teams, the change of a team, and the role proposals that never become a role
/// without the person's yes (P13).
enum TeamsSuite {

    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Tests/teams")

    static let fixtures = ["content-machine", "core-exec-team", "front-desk", "product-design", "product-engineering"]

    /// A fixture's files, as `lampd team check` hands them in.
    static func files(_ name: String) -> [String: String] {
        let base = root.appendingPathComponent(name)
        var out: [String: String] = [:]
        guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey]) else { return out }
        for case let url as URL in walker {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let path = String(url.standardizedFileURL.path.dropFirst(base.standardizedFileURL.path.count + 1))
            out[path] = text
        }
        return out
    }

    static func check(_ files: [String: String], folder: String? = nil) -> TeamCheck { TeamFormat.check(files: files, folder: folder) }

    /// The messages, for a precise comparison.
    static func said(_ c: TeamCheck) -> [String] { c.problems.map(\.description) }

    static func mutate(_ name: String, _ path: String, _ change: (String) -> String?) -> [String: String] {
        var f = files(name)
        if let new = change(f[path] ?? "") { f[path] = new } else { f[path] = nil }
        return f
    }

    static func role(_ slug: String, reportsTo: String?, body: String = "You do the work.") -> String {
        "---\nname: \(slug)\nreportsTo: \(reportsTo ?? "null")\n---\n\n\(body)\n"
    }

    static func minimal(mode: String = "flat", director: String? = nil, roles: [String: String?] = ["lead": nil],
                        manager: String = "lead", extra: String = "") -> [String: String] {
        var f: [String: String] = [
            "TEAM.md": "---\nname: T\ndescription: A team\nschema: agentcompanies/v1\nslug: t\nmanager: agents/\(manager)/AGENTS.md\n---\n\nA team.\n",
            ".lampboard.yaml": "mode: \(mode)\n" + (director.map { "director: \($0)\n" } ?? "") + "account: default\n" + extra,
        ]
        for (slug, boss) in roles { f["agents/\(slug)/AGENTS.md"] = role(slug, reportsTo: boss) }
        return f
    }

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    static let proposal = RoleProposal(role: "growth", name: "Growth", why: "Nobody follows up on the trial sign-ups.",
                                       instructions: "You follow up on each trial sign-up within a day.",
                                       tools: ["mail-drafts"], tokens: 300_000, reportsTo: "ceo", estimatedTokens: 120_000)

    static var exec: TeamPackage { check(files("core-exec-team"), folder: "core-exec-team").team! }

    static let suite = TestSuite("Teams", [

        // MARK: the header reader

        TestCase("Frontmatter: header and body; a nested map at any indent; a list at its key's indent; flow lists and quotes") { t in
            let doc = Frontmatter.parse("""
            ---
            name: "Quoted: yes"
            short: 'it''s'
            reportsTo: null
            skills:
            - a
            - b
            flow: [x, "y", 3]
            roles:
                cto:
                    tokens: 1500
            ---

            The body.
            """)
            t.expect(doc.hasFrontmatter, "a header")
            t.expectEqual(doc.fields["name"]?.text, "Quoted: yes")
            t.expectEqual(doc.fields["short"]?.text, "it's")
            t.expect(doc.fields["reportsTo"]?.isNull == true, "null is null")
            t.expectEqual(doc.fields["skills"]?.texts, ["a", "b"])
            t.expectEqual(doc.fields["flow"], .list([.string("x"), .string("y"), .number(3)]))
            t.expectEqual(doc.fields["roles"]?.map?["cto"]?.map?["tokens"]?.int, 1500)
            t.expectEqual(doc.body, "The body.")
        },

        TestCase("Frontmatter: no header, or one never closed, is a body with no fields") { t in
            t.expect(!Frontmatter.parse("# Title\n\ntext").hasFrontmatter, "no header")
            let open = Frontmatter.parse("---\nname: x\n\nno end")
            t.expect(!open.hasFrontmatter, "a header never closed is none")
            t.expect(open.fields.isEmpty, "and has no fields")
        },

        // MARK: the five example teams

        TestCase("Piece 12: the five example teams are valid, each with its mode, director and account") { t in
            for name in fixtures {
                let c = check(files(name), folder: name)
                t.expect(c.isValid, "\(name): \(said(c))")
            }
            let modes = fixtures.compactMap { check(files($0), folder: $0).team }.map { "\($0.slug):\($0.mode.rawValue):\($0.director ?? "-")" }
            t.expectEqual(modes, ["content-machine:flat:-", "core-exec-team:org:ceo", "front-desk:flat:-",
                                  "product-design:flat:-", "product-engineering:org:cto"])
        },

        TestCase("Piece 12: a team as read — its chart, its skills, its tasks, each role's settings") { t in
            let team = exec
            t.expectEqual(team.roles.map(\.slug), ["ceo", "cto", "qa"])
            t.expectEqual(team.manager, "ceo")
            t.expectEqual(team.role("qa")?.reportsTo, "cto")
            t.expectEqual(team.role("cto")?.settings.runs, .task, "a ready-made team runs as lampd's tasks (J3)")
            t.expectEqual(team.role("cto")?.settings.permissions, .deny, "and skips nothing (J3, T-F24)")
            t.expectEqual(team.role("cto")?.settings.tokens, 1_500_000)
            t.expectEqual(team.role("qa")?.settings.permissions, .deny, "a role the sidecar leaves out denies, never asks")
            t.expect(team.role("ceo")?.instructions.hasPrefix("You lead") == true, "the body is the instructions")
            t.expectEqual(team.account, "default")
            t.expectEqual(team.tasks, 1)
            t.expectEqual(team.recurring, 1)
            let content = check(files("content-machine"), folder: "content-machine").team
            t.expectEqual(content?.localSkills, ["content-calendar"])
        },

        TestCase("Piece 12: a timer on the Mac is allowed and said — the Mac sleeps") { t in
            // The catalog asks for no Mac (J3): the person's own file does.
            var mine = files("front-desk")
            mine[".lampboard.yaml"] = mine[".lampboard.yaml"]!.replacingOccurrences(of: "    tokens: 200000\n", with: "    tokens: 200000\n    host: mac\n")
            let c = check(mine, folder: "front-desk")
            t.expect(c.isValid, "\(said(c))")
            t.expectEqual(c.notes.map(\.description),
                          [".lampboard.yaml: roles.front-desk asks for a timer on the Mac, which sleeps: kept, and nothing starts it yet"])
        },

        // MARK: precise errors

        TestCase("Validator: no TEAM.md, or no sidecar, says what the file is for") { t in
            var f = files("front-desk")
            f["TEAM.md"] = nil
            t.expectEqual(said(check(f)), ["TEAM.md: is missing: a team folder starts with TEAM.md, naming the team and its manager"])
            let g = mutate("front-desk", ".lampboard.yaml") { _ in nil }
            t.expectEqual(said(check(g, folder: "front-desk")),
                          [".lampboard.yaml: is missing: it says the mode (flat or org), the director, and the account"])
        },

        TestCase("Validator: the header's own fields — name, description, schema, slug against the folder") { t in
            let f = mutate("front-desk", "TEAM.md") { $0.replacingOccurrences(of: "schema: agentcompanies/v1\n", with: "")
                .replacingOccurrences(of: "slug: front-desk", with: "slug: Front_Desk") }
            t.expectEqual(said(check(f, folder: "front-desk")), [
                "TEAM.md: schema must be agentcompanies/v1",
                "TEAM.md: the team's slug \"Front_Desk\" is not a lowercase slug (words joined by -)",
                "TEAM.md: slug \"Front_Desk\" does not match its folder \"front-desk\"",
            ])
        },

        TestCase("Validator: the manager must be a role inside the folder; nothing is fetched from outside") { t in
            let out = mutate("front-desk", "TEAM.md") { $0.replacingOccurrences(of: "manager: agents/front-desk/AGENTS.md",
                                                                              with: "manager: ../other/agents/x/AGENTS.md") }
            t.expectEqual(said(check(out, folder: "front-desk")), ["TEAM.md: a reference leaves the team folder: ../other/agents/x/AGENTS.md"])
            let ghost = mutate("front-desk", "TEAM.md") { $0.replacingOccurrences(of: "manager: agents/front-desk/AGENTS.md",
                                                                                with: "manager: agents/boss/AGENTS.md") }
            t.expectEqual(said(check(ghost, folder: "front-desk")),
                          ["TEAM.md: manager must be a role's AGENTS.md inside the team folder: agents/boss/AGENTS.md"])
            let remote = mutate("product-design", "TEAM.md") { $0.replacingOccurrences(of: "  - projects/product-design/PROJECT.md",
                                                                                     with: "  - https://example.com/TEAM.md") }
            t.expectEqual(said(check(remote, folder: "product-design")),
                          ["TEAM.md: https://example.com/TEAM.md is outside the folder: nothing is fetched, copy the file into the team folder"])
        },

        TestCase("Validator: a role is its folder — misplaced, renamed, without a name or instructions, or choosing its own account") { t in
            var f = files("product-engineering")
            f["AGENTS.md"] = "---\nname: X\n---\n\nhi\n"
            f["agents/qa/AGENTS.md"] = "---\nname: QA\nslug: tester\nreportsTo: cto\naccount: other\n---\n"
            f["agents/senior-coder/AGENTS.md"] = "---\nreportsTo: cto\n---\n\nCode.\n"
            t.expectEqual(said(check(f, folder: "product-engineering")), [
                "AGENTS.md: a role lives at agents/<role>/AGENTS.md, not here",
                "agents/qa/AGENTS.md: slug \"tester\" does not match its folder \"qa\"",
                "agents/qa/AGENTS.md: has no instructions: the text under the header is what the role reads",
                "agents/qa/AGENTS.md: a role does not choose its account: it runs on the team's (.lampboard.yaml)",
                "agents/senior-coder/AGENTS.md: the header needs a name",
            ])
        },

        TestCase("Validator: the chart — an unknown boss, a loop, a chart too deep") { t in
            let unknown = mutate("core-exec-team", "agents/qa/AGENTS.md") { $0.replacingOccurrences(of: "reportsTo: cto", with: "reportsTo: cfo") }
            t.expectEqual(said(check(unknown, folder: "core-exec-team")),
                          ["agents/qa/AGENTS.md: reportsTo names \"cfo\", which is not a role of this team"])
            let loop = minimal(roles: ["lead": nil, "a": "b", "b": "a"])
            t.expectEqual(said(check(loop)), ["agents/a/AGENTS.md: reportsTo goes round in a loop: a → b → a"])
            var chain: [String: String?] = ["lead": nil]
            for i in 1...10 { chain["r\(i)"] = i == 1 ? "lead" : "r\(i - 1)" }
            let deep = check(minimal(roles: chain))
            t.expect(said(deep).contains("agents/r9/AGENTS.md: is more than 8 levels below the top of the chart"), "\(said(deep))")
            t.expect(!said(deep).contains { $0.hasPrefix("agents/r8/") }, "eight levels are allowed")
        },

        TestCase("Validator: Org chart needs its director at the top; Flat has none") { t in
            let none = mutate("core-exec-team", ".lampboard.yaml") { $0.replacingOccurrences(of: "director: ceo\n", with: "") }
            t.expectEqual(said(check(none, folder: "core-exec-team")),
                          [".lampboard.yaml: an org chart team needs its director: the role that filters what reaches the person"])
            let low = mutate("core-exec-team", ".lampboard.yaml") { $0.replacingOccurrences(of: "director: ceo", with: "director: cto") }
            t.expectEqual(said(check(low, folder: "core-exec-team")),
                          [".lampboard.yaml: the director heads the chart: TEAM.md's manager is \"ceo\", not \"cto\""])
            let flat = mutate("content-machine", ".lampboard.yaml") { $0.replacingOccurrences(of: "mode: flat", with: "mode: flat\ndirector: content-lead") }
            t.expectEqual(said(check(flat, folder: "content-machine")),
                          [".lampboard.yaml: a flat team has no director: the roles wake by task (choose mode: org for a director)"])
            let loose = mutate("core-exec-team", "agents/qa/AGENTS.md") { $0.replacingOccurrences(of: "reportsTo: cto", with: "reportsTo: null") }
            t.expectEqual(said(check(loose, folder: "core-exec-team")),
                          ["agents/qa/AGENTS.md: reports to nobody: in an org chart every role reports, up its chain, to the director"])
        },

        TestCase("Validator: the sidecar's own words — an unknown setting, a mode, an account") { t in
            let f = mutate("front-desk", ".lampboard.yaml") { _ in "mode: tree\naccount: two words\ncolour: blue\n" }
            t.expectEqual(said(check(f, folder: "front-desk")), [
                ".lampboard.yaml: colour is not a setting here (schema, mode, director, account, budget, origin, roles)",
                ".lampboard.yaml: mode must be flat or org",
                ".lampboard.yaml: account must name the account the roles run on: letters, digits, . _ @ + -",
            ])
        },

        TestCase("I11: the settings that mean nothing together are refused, each with its reason") { t in
            let f = mutate("front-desk", ".lampboard.yaml") { _ in """
                mode: flat
                account: default
                roles:
                  front-desk:
                    wake: timer
                    runs: terminal
                    permissions: ask
                    color: red
                  ghost:
                    agent: claude
                """ }
            t.expectEqual(said(check(f, folder: "front-desk")), [
                ".lampboard.yaml: roles.front-desk.color is not a setting (agent, wake, every, runs, permissions, tokens, host, check)",
                ".lampboard.yaml: roles.front-desk: a timer role says how often (every: minutes)",
                ".lampboard.yaml: roles.front-desk: a role that ends with its terminal cannot wake on a timer",
                ".lampboard.yaml: roles.ghost is not a role of this team",
            ])
            let ask = mutate("front-desk", ".lampboard.yaml") { _ in
                "mode: flat\naccount: default\nroles:\n  front-desk:\n    permissions: ask\n    agent: robot\n    every: 5\n    tokens: -3\n" }
            t.expectEqual(said(check(ask, folder: "front-desk")), [
                ".lampboard.yaml: roles.front-desk.agent must be one of claude, codex, gemini, consult, antigravity, opencode, command, \(NousNames.word)",
                ".lampboard.yaml: roles.front-desk.tokens must be a whole number of tokens a week",
                ".lampboard.yaml: roles.front-desk.every: only a timer role wakes every so often",
                ".lampboard.yaml: roles.front-desk.permissions: ask is only for a role in a session open in front of the person; skip or deny",
            ])
            let consult = mutate("front-desk", ".lampboard.yaml") { _ in
                "mode: flat\naccount: default\nroles:\n  front-desk:\n    agent: consult\n    permissions: deny\n    account: other\n" }
            t.expectEqual(said(check(consult, folder: "front-desk")), [
                ".lampboard.yaml: roles.front-desk.account: a role runs on the team's account, never its own",
                ".lampboard.yaml: roles.front-desk.permissions: a consult role runs no tools, so it has no permissions",
            ])
        },

        TestCase("Validator: a starter task or project naming nobody of the team") { t in
            let f = mutate("product-design", "projects/product-design/tasks/weekly-design-review/TASK.md") {
                $0.replacingOccurrences(of: "assignee: ux-designer", with: "assignee: intern")
                    .replacingOccurrences(of: "project: product-design", with: "project: somewhere") }
            t.expectEqual(said(check(f, folder: "product-design")), [
                "projects/product-design/tasks/weekly-design-review/TASK.md: assignee names \"intern\", which is not a role of this team",
                "projects/product-design/tasks/weekly-design-review/TASK.md: project names \"somewhere\", which is not a project of this team",
            ])
        },

        // MARK: Change team

        TestCase("Change team: the diff before applying — who enters, leaves, changes; who inherits a leaving role's items") { t in
            let old = exec
            var new = old
            new.roles.removeAll { $0.slug == "qa" }
            new.roles.append(TeamRole(slug: "writer", name: "Writer", title: nil, reportsTo: "ceo", skills: [],
                                      instructions: "Write.", settings: RoleSettings()))
            new.roles[1].settings.tokens = 900_000
            let diff = TeamDiff(from: old, to: new)
            t.expectEqual(diff.entering, ["writer"])
            t.expectEqual(diff.leaving, ["qa"])
            t.expectEqual(diff.changing, ["cto"])
            t.expect(!diff.teamChanged, "same mode, director, account")
            t.expectEqual(diff.heir(in: new), "ceo")
            var flat = new
            flat.mode = .flat
            flat.director = nil
            t.expectEqual(TeamDiff(from: old, to: flat).heir(in: flat), "you")
            t.expect(TeamDiff(from: old, to: old).isEmpty, "the same team changes nothing")
        },

        // MARK: role proposals (piece 15, P13)

        TestCase("Piece 15: a proposal is checked against the team it would join") { t in
            t.expect(proposal.problems(joining: exec).isEmpty, "\(proposal.problems(joining: exec))")
            var bad = proposal
            bad.role = "QA Lead"
            bad.why = " "
            bad.tokens = 0
            bad.reportsTo = "cfo"
            t.expectEqual(bad.problems(joining: exec), [
                "role \"QA Lead\" is not a lowercase slug (words joined by -)", "say why the team needs it",
                "the budget is a number of tokens a week, above zero", "reportsTo names \"cfo\", which is not a role of core-exec-team",
            ])
            var again = proposal
            again.role = "qa"
            again.reportsTo = nil
            t.expectEqual(again.problems(joining: exec), ["qa is already a role of core-exec-team",
                                                          "in an org chart the new role reports to someone (reportsTo)"])
        },

        TestCase("P13: the proposal's item has two options and no default, no deadline, nothing to run") { t in
            let item = proposal.item(id: "hire-growth", project: "shop", by: "ceo", account: "default", now: t0)
            t.expectEqual(item.kind, .roleProposal)
            t.expectEqual(item.options.map(\.id), ["add", "not_now"])
            t.expect(item.recommended == nil, "no option is the default")
            t.expect(item.deadline == nil && item.act == nil, "no deadline, nothing frozen")
            t.expectEqual(item.proposal, proposal)
            t.expectNil(RoleProposal.refusal(item))
            var withDefault = item
            withDefault.options[0].recommended = true
            t.expectEqual(RoleProposal.refusal(withDefault), "a role proposal has no default: nothing is recommended")
            var withDeadline = item
            withDeadline.deadline = at(60)
            t.expectNotNil(RoleProposal.refusal(withDeadline))
        },

        TestCase("P13: in the Registro it never becomes a role by itself — not at a deadline, not after a week") { t in
            let item = proposal.item(id: "hire", project: "shop", by: "ceo", account: "default", now: t0)
            var state = RegistroState(events: [RegistroEvent(at: t0, .created(item))])
            t.expectEqual(RoleProposal.stage(of: state["hire"]!), .proposed)
            let situation = RegistroDeadline.Situation(now: at(30 * 24 * 60), enabledProjects: ["shop"], brakeReady: true,
                                                       stopped: false, seqNow: nil, precondition: { _ in true })
            t.expect(RegistroDeadline.decide(state["hire"]!, situation) != .executed, "no deadline runs a proposal")
            for event in RegistroSweep.due(state, now: at(7 * 24 * 60)) { state.apply(event) }
            t.expectEqual(RoleProposal.stage(of: state["hire"]!), .notNow)
        },

        TestCase("P13: only the person's «add» is a yes; Not now, words, or taking it back are not") { t in
            func stage(_ change: RegistroEvent.Change) -> RoleProposal.Stage? {
                let item = proposal.item(id: "hire", project: "shop", by: "ceo", account: "default", now: t0)
                let state = RegistroState(events: [RegistroEvent(at: t0, .created(item)), RegistroEvent(at: at(5), change)])
                return RoleProposal.stage(of: state["hire"]!)
            }
            t.expectEqual(stage(.answered(item: "hire", option: "add", text: nil, seq: nil, device: "phone")), .preparing)
            t.expectEqual(stage(.answered(item: "hire", option: "not_now", text: nil, seq: nil, device: "phone")), .notNow)
            t.expectEqual(stage(.answered(item: "hire", option: nil, text: "maybe next month", seq: nil, device: "mac")), .revisionRequested, "words are what to change of it (T-H08)")
            t.expectEqual(stage(.withdrawn(item: "hire", by: "ceo")), .withdrawn)
        },

        TestCase("P13: a yes is the same from any device, and so is a no: the node makes the role (D234)") { t in
            let item = proposal.item(id: "p1", project: "core-exec-team", by: "ceo", account: "default", now: at(0))
            guard let open = RegistroState(events: [RegistroEvent(at: at(0), .created(item))])["p1"] else { return t.fail("not there") }
            func refused(_ option: String?, _ device: String) -> String? {
                open.answerRefusal(option: option, text: option == nil ? "no" : nil, seq: nil, device: device, stuck: false, at: at(1))
            }
            for device in ["phone", "iphone-1", "d1", "mac"] {
                t.expectNil(refused("add", device), device)
                t.expectNil(refused("not_now", device), device)
                t.expectNil(refused(nil, device), device)
            }
            t.expect(item.options.first?.detail?.contains("written into the team on its machine") == true, "and its option says what a yes does: \(item.options.first?.detail ?? "-")")
        },

        TestCase("Piece 15: the life of a proposal — only the person approves; the «hello» check decides ready or failed") { t in
            func go(_ s: RoleProposal.Stage, _ c: RoleProposal.Command, _ a: RoleProposal.Actor = .person, now: Date = at(1)) -> RoleProposal.Stage? {
                try? RoleProposal.transition(s, c, by: a, proposedAt: t0, now: now).get()
            }
            t.expectEqual(go(.proposed, .approve), .preparing)
            t.expectNil(go(.proposed, .approve, .agent("ceo")), "an agent never says yes for the person")
            t.expectNil(go(.proposed, .approve, .rule))
            t.expectEqual(go(.preparing, .complete, .agent("setup")), .verifying)
            t.expectEqual(go(.verifying, .complete, .agent("setup")), .ready)
            t.expectEqual(go(.verifying, .fail, .agent("setup")), .failed)
            t.expectEqual(go(.failed, .retry), .preparing)
            t.expectNil(go(.failed, .retry, .agent("setup")))
            t.expectNil(go(.proposed, .notNow, .rule), "not before the week")
            t.expectEqual(go(.proposed, .notNow, .rule, now: at(7 * 24 * 60)), .notNow)
            t.expectEqual(go(.proposed, .withdraw, .agent("ceo")), .withdrawn)
            // theirs: server/src/services/approvals.ts#requestRevision, resubmit at dadbc495
            t.expectEqual(go(.proposed, .requestRevision), .revisionRequested)
            t.expectNil(go(.proposed, .requestRevision, .agent("ceo")), "the person's to ask")
            t.expectNil(go(.proposed, .requestRevision, .rule))
            for stage in RoleProposal.Stage.allCases where stage != .proposed { t.expectNil(go(stage, .requestRevision), "only what is proposed: \(stage)") }
            t.expectEqual(go(.revisionRequested, .resubmit, .agent("ceo")), .proposed)
            t.expectEqual(go(.revisionRequested, .resubmit), .proposed)
            t.expectNil(go(.revisionRequested, .resubmit, .rule))
            for stage in RoleProposal.Stage.allCases where stage != .revisionRequested { t.expectNil(go(stage, .resubmit, .agent("ceo")), "only one whose changes were asked for: \(stage)") }
            t.expectEqual(go(.revisionRequested, .approve), .preparing)
            t.expectNil(go(.revisionRequested, .approve, .agent("ceo")))
            t.expectEqual(go(.revisionRequested, .reject), .rejected)
            t.expectEqual(go(.revisionRequested, .withdraw, .agent("ceo")), .withdrawn)
            t.expectEqual(RoleProposal.Stage.allCases.filter(\.isFinal), [.ready, .rejected, .notNow, .withdrawn])
            t.expectEqual(Set(RoleProposal.Stage.allCases.map(\.words)).count, RoleProposal.Stage.allCases.count, "each said in its own words")
            t.expectNil(go(.ready, .approve))
            t.expectNil(go(.rejected, .approve))
            t.expect(RoleProposal.Stage.ready.isFinal && !RoleProposal.Stage.failed.isFinal, "a failed check can be tried again")
        },

        TestCase("Piece 15: in an org chart a role's proposal goes to the director, its payload with it; the line reads back") { t in
            let item = proposal.item(id: "hire", project: "shop", by: "qa", account: "default", now: t0)
            guard case .toDirector(let blocked) = RegistroRouting.admit(item, mode: .org, director: "ceo") else {
                return t.fail("a role's proposal reached the person")
            }
            t.expectEqual(blocked.waiting, .approval)
            t.expectEqual(blocked.proposal?.role, "growth")
            let data = try? JSONEncoder().encode(RegistroEvent(at: t0, .created(item)))
            let back = data.flatMap { try? JSONDecoder().decode(RegistroEvent.self, from: $0) }
            t.expectEqual(back, RegistroEvent(at: t0, .created(item)))
        },

        TestCase("A line written before proposals had a payload still reads") { t in
            let old = RegistroItem(id: "q", kind: .question, title: "q", owner: ItemOwner(project: "p"), account: "a", author: "agent",
                                   source: ItemSource(text: "q", via: "lampd item"), createdAt: t0)
            guard let data = try? JSONEncoder().encode(old),
                  var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return t.fail("not encoded") }
            object["proposal"] = nil
            let line = try? JSONSerialization.data(withJSONObject: object)
            t.expectEqual(line.flatMap { try? JSONDecoder().decode(RegistroItem.self, from: $0) }, old)
        },
    ])
}
