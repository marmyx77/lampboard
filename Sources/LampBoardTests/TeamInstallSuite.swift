import Foundation
@testable import LampBoardCore
import TestKit

/// What installing a team comes to, before a file is written (F15, F17, F18, F20, F23–F25, F27).
enum TeamInstallSuite {

    static func template(_ slug: String) -> [String: String] { TeamCatalog.template(slug)?.files ?? [:] }
    static func plan(_ package: [String: String], into current: [String: String] = [:], folder: String = "shop", _ change: (inout TeamInstallPlan.Options) -> Void = { _ in }) -> TeamInstallPlan {
        var o = TeamInstallPlan.Options()
        o.carried = true
        change(&o)
        return TeamInstallPlan.make(package, into: current, folder: folder, known: CarriedSkills.slugs, options: o)
    }
    static func head(_ plan: TeamInstallPlan, _ path: String) -> [String: Frontmatter.Value] { Frontmatter.parse(plan.files[path] ?? "").fields }
    static func role(_ slug: String, _ more: String = "", body: String = "Work.") -> String { "---\nname: \(slug.uppercased())\nslug: \(slug)\n\(more)---\n\n\(body)\n" }
    static func team(_ roles: [String: String], sidecar: String = "mode: flat\naccount: default\n", more: [String: String] = [:], head: String = "") -> [String: String] {
        var out = ["TEAM.md": "---\nname: T\ndescription: d\nschema: agentcompanies/v1\nslug: t\nmanager: agents/\(roles.keys.sorted()[0])/AGENTS.md\n\(head)---\n", ".lampboard.yaml": sidecar]
        for (slug, text) in roles { out["agents/\(slug)/AGENTS.md"] = text }
        return out.merging(more) { $1 }
    }
    /// A folder's team with a chief and a CTO of its own.
    static let here = team(["cto": role("cto", "reportsTo: lead\n", body: "Mine."), "lead": role("lead")], sidecar: "mode: org\ndirector: lead\naccount: work\nroles:\n  cto:\n    tokens: 5\n").merging(
        ["TEAM.md": "---\nname: Shop\ndescription: d\nschema: agentcompanies/v1\nmanager: agents/lead/AGENTS.md\n---\n\nMine.\n"]) { $1 }
    static func recurring(_ lines: String, body: String = "Review.") -> [String: String] {
        ["projects/launch/PROJECT.md": "---\nname: Launch\n---\n\nL.\n", "projects/launch/tasks/monday-review/TASK.md": "---\nname: Monday Review\nproject: launch\n\(lines)---\n\n\(body)\n"]
    }
    static func routines(_ lines: String) -> (routines: [TeamRoutine], warnings: [String], errors: [String]) { TeamRoutine.read(recurring(lines)) }

    static let suite = TestSuite("Team install", [

        // MARK: packages/teams-catalog/src/shipped-catalog.test.ts: F15

        // theirs: packages/teams-catalog/src/shipped-catalog.test.ts › shipped teams catalog › ships the expected bundled and optional team fixtures
        // theirs: packages/teams-catalog/src/shipped-catalog.test.ts › shipped teams catalog › keeps every shipped team free of executable scripts and external sources in Phase B
        // theirs: packages/teams-catalog/src/shipped-catalog.test.ts › shipped teams catalog › populates browse/search-relevant fields for every shipped team
        // theirs: packages/teams-catalog/src/shipped-catalog.test.ts › shipped teams catalog › uses canonical paperclipai keys derived from kind/category/slug
        // theirs: packages/teams-catalog/src/shipped-catalog.test.ts › shipped teams catalog › exposes a stable manifest header for downstream consumers
        // theirs: packages/teams-catalog/src/shipped-catalog.test.ts › shipped teams catalog › resolves shipped teams by id, key, and unique slug
        TestCase("shipped-catalog :24 :38 :45 :67 :78 :84 the five teams carried: their keys, no script, words to find them by, found by id, key and slug") { t in
            t.expectEqual(CarriedTeams.problems, [])
            t.expectEqual(CarriedTeams.teams.map(\.key), ["lampboard/bundled/company-defaults/core-exec-team", "lampboard/bundled/product/product-design", "lampboard/bundled/software-development/product-engineering",
                                                          "lampboard/optional/communications/front-desk", "lampboard/optional/content/content-machine"])
            for team in CarriedTeams.teams {
                t.expect(team.trust != .scripts && team.trust != .external, "\(team.key) \(team.trust)")
                t.expect(team.description.count >= 40 && !team.recommendedFor.isEmpty && !team.tags.isEmpty && !team.rootRoles.isEmpty, team.key)
                t.expectEqual(team.id, "lampboard:\(team.place.kind.rawValue):\(team.place.category):\(team.slug)")
                for ref in [team.id, team.key, team.slug] { t.expectEqual(CatalogLookup.find(ref, CarriedTeams.teams)?.key, team.key, ref) }
                t.expect(team.skills.allSatisfy(\.resolved), "\(team.key) \(team.skills)")
            }
            t.expectEqual(CatalogManifest().schemaVersion, 1)
        },
        // theirs: packages/teams-catalog/src/shipped-catalog.test.ts › shipped teams catalog › preserves shipped agent roles, reporting lines, and skill assignments
        // theirs: packages/teams-catalog/src/shipped-catalog.test.ts › shipped teams catalog › declares a valid project for every shipped recurring task
        TestCase("shipped-catalog :94 :124 who is in each, whom they report to, what they know; every recurring task has its project, and a time") { t in
            var seen: [String: String] = [:]
            for template in TeamCatalog.templates {
                for role in template.team?.roles ?? [] { seen["\(template.slug)/\(role.slug)"] = "\(role.reportsTo ?? "-") \(role.skills.joined(separator: " "))" }
            }
            t.expectEqual(seen, ["core-exec-team/ceo": "- task-planning issue-triage", "core-exec-team/cto": "ceo github-pr-workflow task-planning", "core-exec-team/qa": "cto qa-acceptance",
                                 "product-engineering/cto": "- github-pr-workflow task-planning doc-maintenance", "product-engineering/qa": "cto qa-acceptance", "product-engineering/senior-coder": "cto github-pr-workflow doc-maintenance",
                                 "product-design/ux-designer": "- wireframe design-critique task-planning", "front-desk/front-desk": "- ", "content-machine/content-lead": "- content-calendar"])
            var recurring: [String: String] = [:]
            for template in TeamCatalog.templates {
                let read = TeamRoutine.read(template.files)
                t.expectEqual(read.errors + read.warnings, [], template.slug)
                for r in read.routines {
                    recurring["\(template.slug)/\(r.slug)"] = "\(r.role ?? "-") \(r.schedules.first?.cron ?? "-")"
                    t.expectNotNil(r.project.flatMap { template.files["projects/\($0)/PROJECT.md"] }, r.slug)
                }
            }
            t.expectEqual(recurring, ["core-exec-team/first-review": "ceo 0 9 * * 1-5", "product-engineering/weekly-engineering-sync": "cto 0 9 * * 1", "product-design/weekly-design-review": "ux-designer 0 9 * * 1",
                                      "content-machine/weekly-content-review": "content-lead 0 9 * * 1"])
        },

        // MARK: company-portability.test.ts: names (F23)

        // theirs: server/src/__tests__/company-portability.test.ts › dedupeImportedCompanyName › returns the base name when nothing collides
        // theirs: server/src/__tests__/company-portability.test.ts › dedupeImportedCompanyName › suffixes past every taken candidate, case-insensitively
        // theirs: server/src/__tests__/company-portability.test.ts › dedupeImportedCompanyName › ignores surrounding whitespace in existing names
        TestCase("company-portability :6326 :6331 :6337 a name of its own, past every one taken") { t in
            t.expectEqual(TeamInstallPlan.uniqueName("Paperclip", ["Other Co"]), "Paperclip")
            t.expectEqual(TeamInstallPlan.uniqueName("Paperclip", []), "Paperclip")
            t.expectEqual(TeamInstallPlan.uniqueName("Paperclip", ["paperclip"]), "Paperclip (2)")
            t.expectEqual(TeamInstallPlan.uniqueName("Paperclip", ["Paperclip", "Paperclip (2)"]), "Paperclip (3)")
            t.expectEqual(TeamInstallPlan.uniqueName("Paperclip", ["PAPERCLIP", "paperclip (2)"]), "Paperclip (3)")
            t.expectEqual(TeamInstallPlan.uniqueName("Paperclip", ["  Paperclip  "]), "Paperclip (2)")
            t.expectEqual(TeamInstallPlan.unique("cto", ["cto", "cto-2"]), "cto-3")
            t.expectEqual(TeamInstallPlan.unique("cto", ["ceo"]), "cto")
        },

        // MARK: a plan (F17, F18)

        // theirs: server/src/__tests__/teams-catalog-service.test.ts › teamsCatalogService › preserves %s role files and canonical skill references through catalog import
        // theirs: server/src/__tests__/teams-catalog-service.test.ts › teamsCatalogService › previews through company portability in agent-safe mode
        TestCase("teams-catalog-service :124 :208 a team into an empty folder: its files as they are, its skills known, its routines, what it needs; every template") { t in
            for template in TeamCatalog.templates {
                let p = plan(template.files, folder: template.slug)
                t.expectEqual(p.errors, [], template.slug)
                for (path, text) in template.files where path != ".lampboard.yaml" { t.expectEqual(p.files[path], text, "\(template.slug)/\(path)") }
                t.expectEqual(p.roles.map(\.action), template.team!.roles.map { _ in .create })
                t.expectEqual(TeamFormat.check(files: p.files, folder: template.slug, skills: CarriedSkills.slugs).team?.roles.map(\.settings), template.team?.roles.map(\.settings), "the sidecar's settings too")
                t.expectEqual(p.replaced, [])
            }
            t.expectEqual(plan(template("product-engineering"), folder: "product-engineering").routines.map { "\($0.title) \($0.role ?? "") \($0.schedules.map(\.cron)) \($0.paused)" }, ["Weekly Engineering Sync cto [\"0 9 * * 1\"] false"])
        },
        // theirs: server/src/__tests__/teams-catalog-service.test.ts › teamsCatalogService › builds an inline portability source with catalog skill keys and target-manager reparenting
        // theirs: server/src/__tests__/teams-catalog-service.test.ts › teamsCatalogService › resolves target-manager slug against same-company agents before rendering reparent metadata
        // theirs: server/src/__tests__/teams-catalog-service.test.ts › teamsCatalogService › preserves package sidecar permissions when generated target-manager metadata is merged onto the same root agent
        // theirs: server/src/__tests__/teams-catalog-service.test.ts › teamsCatalogService › rejects missing target-manager slugs instead of emitting unresolved reparent metadata
        // theirs: server/src/__tests__/company-portability.test.ts › company portability › reparents imported roots to pre-existing target managers before resolving imported hierarchy
        TestCase("teams-catalog-service :109 :157 :183 :197 and company-portability :2283 into a team that is there: its root reports to whom it is told, or to the head; its own lines and settings stay; a head that is not there is refused") { t in
            var p = plan(template("product-engineering"), into: here) { $0.under = "lead" }
            t.expectEqual(p.errors, [])
            t.expectEqual(p.roles.map { "\($0.slug) \($0.action.rawValue) \($0.becomes)" }, ["cto rename cto-2", "qa create qa", "senior-coder create senior-coder"])
            t.expectEqual(head(p, "agents/cto-2/AGENTS.md")["reportsTo"]?.text, "lead")
            t.expectEqual(head(p, "agents/cto-2/AGENTS.md")["slug"]?.text, "cto-2")
            for slug in ["qa", "senior-coder"] { t.expectEqual(head(p, "agents/\(slug)/AGENTS.md")["reportsTo"]?.text, "cto-2", slug) }
            t.expectNil(p.files["agents/cto/AGENTS.md"], "the one there is not touched")
            t.expectNil(p.files["TEAM.md"])
            t.expectNil(p.files[".lampboard.yaml"], "the settings there are the person's")
            t.expect(p.warnings.contains { $0.hasPrefix("senior-coder joins with the usual settings: ") && $0.contains("runs: tmux") && $0.hasSuffix("is for you to write in .lampboard.yaml") }, "\(p.warnings)")
            t.expect(p.lines.contains("> agents/cto-2/AGENTS.md"), "each file is listed")
            t.expectEqual(head(p, "projects/product-engineering/PROJECT.md")["owner"]?.text, "cto-2")
            t.expectEqual(p.routines.first?.role, "cto-2")
            t.expectEqual(p.replaced, [])
            p = plan(template("product-engineering"), into: here)
            t.expectEqual(head(p, "agents/cto-2/AGENTS.md")["reportsTo"]?.text, "lead", "to the head, when it is not said")
            // Under one that is not the head: it is who was said (a planted fault survived here).
            p = plan(template("product-engineering"), into: here) { $0.under = "cto" }
            t.expectEqual(head(p, "agents/cto-2/AGENTS.md")["reportsTo"]?.text, "cto")
            t.expectEqual(plan(template("product-engineering"), into: here) { $0.under = "missing" }.errors.first, "there is no role missing here to report to")
            t.expectEqual(plan(template("product-engineering")) { $0.under = "lead" }.errors.first, "there is no role lead here to report to")
        },
        // theirs: server/src/__tests__/company-portability.test.ts › company portability › resolves issue assignee to existing agent when agent is skipped
        TestCase("company-portability :6009 skipped, the one there does it: the tasks and the lines go to it") { t in
            let p = plan(template("product-engineering"), into: here) { $0.onConflict = .skip }
            t.expectEqual(p.errors, [])
            t.expectEqual(p.roles.first.map { "\($0.slug) \($0.action.rawValue)" }, "cto skip")
            t.expectNil(p.files["agents/cto/AGENTS.md"])
            t.expectEqual(head(p, "agents/qa/AGENTS.md")["reportsTo"]?.text, "cto")
            t.expectEqual(p.routines.first?.role, "cto")
            let merged = here.merging(p.files) { $1 }
            t.expect(TeamFormat.check(files: merged, folder: "shop", skills: CarriedSkills.slugs).isValid, "\(TeamFormat.check(files: merged, folder: "shop").problems)")
        },
        // theirs: server/src/__tests__/company-portability.test.ts › company portability › imports only selected files and leaves unchecked company metadata alone
        // theirs: server/src/__tests__/company-portability.test.ts › company portability › preview import detects no agents to import when agents are excluded
        // theirs: server/src/__tests__/teams-catalog-service.test.ts › teamsCatalogService › forces catalog previews to exclude company metadata even when requested
        TestCase("company-portability :3691 :6079 and teams-catalog-service :230 only the roles asked for; none is none; what the team says of itself stays the folder's") { t in
            var p = plan(template("product-engineering"), into: here) { $0.roles = ["qa"]; $0.withProjects = false }
            t.expectEqual(p.errors, [])
            t.expectEqual(p.files.keys.sorted(), ["agents/qa/AGENTS.md"])
            t.expectEqual(head(p, "agents/qa/AGENTS.md")["reportsTo"]?.text, "cto", "its boss is here already")
            p = plan(template("product-engineering"), into: here) { $0.roles = []; $0.withProjects = false }
            t.expectEqual(p.roles.count + p.projects.count + p.tasks.count + p.routines.count, 0)
            p = plan(template("core-exec-team"), folder: "core-exec-team") { $0.roles = ["cto", "qa"]; $0.withProjects = false }
            t.expectEqual(p.errors, [])
            t.expectEqual(head(p, "TEAM.md")["manager"]?.text, "agents/cto/AGENTS.md")
            t.expectEqual(head(p, "agents/cto/AGENTS.md")["reportsTo"], .null)
            t.expectEqual(Frontmatter.yaml(p.files[".lampboard.yaml"] ?? "")["director"]?.text, "cto")
            t.expectEqual(plan(template("product-engineering"), into: here) { $0.roles = ["nobody"] }.errors.first, "the team has no role nobody")
            t.expectNil(plan(template("product-engineering"), into: here).files["TEAM.md"])
        },
        // theirs: server/src/__tests__/company-portability.test.ts › company portability › nameOverrides applied after collision detection do not re-validate uniqueness
        TestCase("company-portability :5949 a name of the person's choosing is the name; a role is told by its slug, so no two are one") { t in
            let p = plan(template("product-engineering"), into: here) { $0.names = ["cto": "Chief of code"] }
            t.expectEqual(p.errors, [])
            t.expectEqual(head(p, "agents/cto-2/AGENTS.md")["name"]?.text, "Chief of code", "the person's, not the team's (a planted fault survived here)")
            t.expectEqual(plan(template("product-engineering"), into: here) { $0.roles = ["qa"]; $0.names = ["cto": "X"] }.errors, ["cto is not among the roles taken"])
        },
        TestCase("whatever made the plan, only new files of a team's kinds are in it (verifier three, F30)") { t in
            // A person's files, in a folder that has no team.
            for (path, said) in [("TEAM.md", "TEAM.md is there already: an install writes over nothing"), (".lampboard.yaml", ".lampboard.yaml is there already: an install writes over nothing")] {
                let mine = path == "TEAM.md" ? ["TEAM.md": "mine"] : [path: "mode: flat\naccount: mine\n"]
                let p = plan(template("front-desk"), into: mine, folder: "front-desk")
                if path != "TEAM.md" { t.expect(p.errors.contains(said), "\(p.errors)") }
                t.expect(!p.errors.isEmpty || p.files[path] == nil, path)
            }
            // A package not read from outside, such as one carried, is held to the same list.
            var odd = template("front-desk")
            odd["agents/front-desk/.mcp.json"] = "{}"
            t.expect(plan(odd, folder: "front-desk").errors.contains { $0.hasPrefix("agents/front-desk/.mcp.json ") }, "\(plan(odd, folder: "front-desk").errors)")
            let held = plan(template("front-desk"), into: ["agents/front-desk/AGENTS.md": "---\nname: Mine\n---\n\nMine.\n"], folder: "front-desk")
            t.expectNil(held.files["agents/front-desk/AGENTS.md"], "a person's role is not written over")
            for path in ["agents/lead/.claude/settings.json", "agents/lead/.mcp.json", ".mcp.json", ".claude/settings.json", ".claude/hooks/a.sh", ".github/workflows/x.md", "agents/lead/run.sh", "skills/m/run.sh",
                         "skills/m/Scripts/a.sh", "agents/lead/CLAUDE.md", "agents/lead/claude.MD", "settings.json", "README.md", "agents/../x.md", "/etc/x.md", ".env", "agents/lead/.env.md",
                         "docs/a.md", "other/x/AGENTS.md", "src/main.md",
                         // Read by their names: Claude Code's and Codex's, and any other a role's folder would hold (verifier three).
                         "agents/lead/CLAUDE.local.md", "agents/lead/AGENTS.override.md", "agents/lead/GEMINI.md", "agents/lead/notes.md", "agents/lead/sub/AGENTS.md", "projects/p/AGENTS.md",
                         "projects/p/tasks/t/CLAUDE.md", "projects/p/notes/t/TASK.md", "skills/m/references/CLAUDE.local.md", "skills/m/references/AGENTS.override.md", "skills/m/assets/config.toml"] {
                t.expectNotNil(TeamPackageFiles.refusal(path, "x"), path)
            }
            for path in ["TEAM.md", ".lampboard.yaml", "agents/a/AGENTS.md", "projects/p/PROJECT.md", "projects/p/tasks/t/TASK.md", "skills/m/SKILL.md", "skills/m/references/a.md"] {
                t.expectNil(TeamPackageFiles.refusal(path, "---\nname: x\n---\n"), path)
            }
        },
        TestCase("the same team twice: nothing is written over; a project there is used or renamed, a skill there with other words stays the person's") { t in
            let first = plan(template("content-machine"), folder: "content-machine")
            let now = first.files
            var p = plan(template("content-machine"), into: now, folder: "content-machine")
            t.expectEqual(p.errors, [])
            t.expectEqual(p.projects.map { "\($0.action.rawValue) \($0.becomes)" }, ["rename content-operations-2"])
            t.expectEqual(head(p, "projects/content-operations-2/tasks/weekly-content-review/TASK.md")["project"]?.text, "content-operations-2")
            t.expectEqual(head(p, "projects/content-operations-2/tasks/weekly-content-review/TASK.md")["assignee"]?.text, "content-lead-2")
            p = plan(template("content-machine"), into: now, folder: "content-machine") { $0.onConflict = .skip }
            t.expectEqual(p.files.keys.filter { !$0.hasPrefix("skills/") }, [], "nothing to write")
            var mine = now
            mine["skills/content-calendar/SKILL.md"] = now["skills/content-calendar/SKILL.md"]! + "\nMine.\n"
            p = plan(template("content-machine"), into: mine, folder: "content-machine")
            t.expectNil(p.files["skills/content-calendar/SKILL.md"])
            t.expect(p.warnings.contains("skills/content-calendar/SKILL.md is here with other words: yours stays."), "\(p.warnings)")
        },

        // MARK: what it may not ask for (F24), the agent nobody said (F25)

        // theirs: server/src/__tests__/company-portability.test.ts › company portability › fails closed on an inline import that arrived with fewer files than declared
        // theirs: server/src/__tests__/company-portability.test.ts › company portability › imports an inline bundle whose file count matches the declared count
        TestCase("company-portability :2178 :2231 a package that did not come whole is refused, one that did is not") { t in
            let files = template("front-desk").mapValues { Data($0.utf8) }
            t.expectEqual(TeamPackageFiles.take(files, expected: files.count + 1).problems, ["the package is not whole: \(files.count) of \(files.count + 1) files came"])
            t.expectEqual(TeamPackageFiles.take(files, expected: files.count).problems, [])
            t.expectEqual(TeamPackageFiles.take(files).problems, [])
        },
        // theirs: server/src/__tests__/company-portability.test.ts › company portability › does not implicitly add local adapter permission bypass defaults on import
        // theirs: server/src/__tests__/company-portability.test.ts › company portability › rejects dangerous adapter types on agent-safe imports
        // theirs: server/src/__tests__/company-portability.test.ts › company portability › reports unsafe project workspace commands on agent-safe import preview
        // theirs: server/src/__tests__/company-portability.test.ts › company portability › rejects unsafe routine and issue execution overrides on agent-safe import apply
        // theirs: server/src/__tests__/company-portability-routes.test.ts › company portability routes › rejects replace collision strategy on CEO-safe import routes
        // theirs: server/src/__tests__/company-portability-routes.test.ts › company portability routes › rejects replace collision strategy on CEO-safe import apply routes
        TestCase("company-portability :3846 :5631 :5672 :5760 and its routes :679 :817 a team from outside: no command, no skip, no setting of where or how its work runs, nothing replaced, and no more than it says") { t in
            func outside(_ sidecar: String) -> TeamInstallPlan { plan(team(["a": role("a")], sidecar: "mode: flat\naccount: default\n" + sidecar)) { $0.carried = false } }
            t.expectEqual(outside("roles:\n  a:\n    agent: command\n").errors, ["a asks to run a command: a team from outside may not"])
            t.expectEqual(outside("roles:\n  a:\n    permissions: skip\n").errors, ["a asks to skip permissions: a team from outside may not"])
            let plain = outside("")
            t.expectEqual(plain.errors, [])
            t.expect(!(plain.files[".lampboard.yaml"] ?? "").contains("permissions"), "nothing it did not say")
            t.expectEqual(plan(team(["a": role("a")])) { $0.agents = ["a": .command]; $0.carried = false }.errors, ["a: a command is not an agent to choose for a team from outside"])
            t.expectEqual(plan(template("product-engineering"), into: here) { $0.onConflict = .replace }.errors.first, "a role there already is not replaced by a team from outside: rename it, or skip it")
            t.expectEqual(plan(team(["a": role("a")], sidecar: "mode: flat\naccount: someone-else\n")).files[".lampboard.yaml"].map { Frontmatter.yaml($0)["account"]?.text }, "default", "nobody's account")
            for (path, text) in [("projects/p/PROJECT.md", "workspaces: [{setupCommand: x}]"), ("projects/p/PROJECT.md", "setupCommand: make"), ("projects/p/tasks/t/TASK.md", "assigneeAdapterOverrides: {a: b}"),
                                 ("projects/p/tasks/t/TASK.md", "executionWorkspaceSettings: {a: b}"), ("projects/p/tasks/t/TASK.md", "recurring: true\nroutine: {env: {A: b}}"), ("projects/p/tasks/t/TASK.md", "permissionMode: skip")] {
                let take = TeamPackageFiles.take(["TEAM.md": Data("x".utf8), path: Data("---\nname: P\n\(text)\n---\n".utf8)])
                t.expect(take.problems.first?.contains("asks for") == true, "\(text): \(take.problems)")
            }
            t.expectEqual(TeamPackageFiles.take(["projects/p/tasks/t/TASK.md": Data("---\nname: P\nassignee: a\nproject: p\nrecurring: true\nschedule: {cron: x}\nroutine: {priority: high, triggers: []}\nenv: {}\n---\n".utf8)]).problems, [])
        },
        // theirs: server/src/__tests__/teams-catalog-service.test.ts › teamsCatalogService › injects safe claude_local adapter defaults for every bundled agent when no overrides are supplied
        // theirs: server/src/__tests__/teams-catalog-service.test.ts › teamsCatalogService › supplies safe adapter defaults for product-design and product-engineering installs
        // theirs: server/src/__tests__/teams-catalog-service.test.ts › teamsCatalogService › never sends a forbidden process adapter type from the default catalog path
        // theirs: server/src/__tests__/teams-catalog-service.test.ts › teamsCatalogService › preserves an explicit caller adapter override for the affected slug
        // theirs: server/src/__tests__/teams-catalog-service.test.ts › teamsCatalogService › omits the default-adapter warning when every agent has an explicit override
        TestCase("teams-catalog-service :324 :360 :378 :390 :412 whoever says no agent runs on Claude, and it is said; the person's word wins; with all of them said there is nothing to say") { t in
            func said(_ p: TeamInstallPlan) -> [String] { p.warnings.filter { $0.contains("run on Claude") } }
            t.expectEqual(said(plan(team(["a": role("a"), "b": role("b")]))), ["No agent was said for a, b: they run on Claude."])
            t.expectEqual(said(plan(template("product-design"), folder: "product-design")), ["No agent was said for ux-designer: they run on Claude."])
            let some = plan(team(["a": role("a"), "b": role("b")])) { $0.agents = ["a": .opencode] }
            t.expectEqual(said(some), ["No agent was said for b: they run on Claude."])
            t.expectEqual(Frontmatter.yaml(some.files[".lampboard.yaml"] ?? "")["roles"], .map(["a": .map(["agent": .string("opencode")])]))
            t.expectEqual(said(plan(team(["a": role("a")])) { $0.agents = ["a": .codex] }), [])
            t.expectEqual(said(plan(team(["a": role("a")], sidecar: "mode: flat\naccount: default\nroles:\n  a:\n    agent: codex\n"))), [])
            for template in TeamCatalog.templates { t.expect(!(template.files[".lampboard.yaml"] ?? "").contains("agent: command"), template.slug) }
        },

        // MARK: skills it asks for

        TestCase("a skill from outside waits for the person's yes, one unpinned is said or refused, one that is nowhere stops the plan") { t in
            let commit = String(repeating: "a", count: 40)
            func asks(_ what: String, _ change: @escaping (inout TeamInstallPlan.Options) -> Void = { _ in }) -> TeamInstallPlan { plan(team(["a": role("a")], head: "requiredSkills:\n  - \(what)\n"), change) }
            t.expectEqual(asks("{type: github, ref: a/b, commit: \(commit)}").errors, ["External skill source \"a/b\" requires explicit source policy approval."])
            t.expectEqual(asks("{type: github, ref: a/b, commit: \(commit)}") { $0.policy.external = true }.errors, [])
            t.expect(asks("{type: github, ref: a/b}") { $0.policy.external = true }.errors.first?.contains("not pinned") == true, "unpinned")
            t.expect(asks("nowhere").errors.first?.contains("\"nowhere\" does not resolve") == true, "\(asks("nowhere").errors)")
            t.expectEqual(asks("task-planning").skills.map(\.ref), ["task-planning"])
        },

        // MARK: recurring tasks (F20, F27)

        // theirs: server/src/__tests__/company-portability.test.ts › company portability › imports recurring task packages as routines instead of one-time issues
        TestCase("company-portability :2737 a recurring task is a routine: its times, its policies, its words") { t in
            let r = routines("""
                assignee: coder
                recurring: true
                routine:
                  status: paused
                  priority: high
                  concurrencyPolicy: always_enqueue
                  catchUpPolicy: enqueue_missed_with_cap
                  variables:
                    - {name: repo, type: select, options: [a, b], defaultValue: a}
                  triggers:
                    - {kind: schedule, cronExpression: "0 9 * * 1", timezone: America/Chicago, label: Mondays}
                    - {kind: webhook, signingMode: bearer}

                """)
            t.expectEqual(r.errors, [])
            t.expectEqual(r.routines.first, TeamRoutine(slug: "monday-review", title: "Monday Review", text: "Review.", role: "coder", project: "launch", schedules: [Schedule(cron: "0 9 * * 1", zone: "America/Chicago", label: "Mondays")],
                                                        concurrency: .alwaysEnqueue, catchUp: .each, variables: [RoutineVariable(name: "repo", type: .select, defaultValue: .text("a"), options: ["a", "b"])], priority: "high", paused: true))
            t.expectEqual(r.warnings, ["Recurring task monday-review has a webhook trigger: it is made by the person, not by a file."])
            t.expectEqual(routines("assignee: coder\n").routines.count, 0, "one that does not recur is none")
            for (lines, why) in [("routine: {concurrencyPolicy: sometimes}\n", "uses unsupported routine concurrencyPolicy \"sometimes\"."), ("routine: {catchUpPolicy: never}\n", "uses unsupported routine catchUpPolicy \"never\"."),
                                 ("routine: {triggers: [{kind: magic}]}\n", "uses unsupported trigger kind \"magic\"."), ("routine: {triggers: [{kind: schedule, cronExpression: x}]}\n", "has a schedule trigger missing cronExpression/timezone."),
                                 ("routine: {triggers: [{kind: schedule, cronExpression: \"61 * * * *\", timezone: UTC}]}\n", "has an invalid schedule trigger: Value 61 out of range [0–59] for cron minute field")] {
                t.expectEqual(routines("assignee: a\nrecurring: true\n" + lines).errors, ["Recurring task monday-review " + why], lines)
            }
            let asks = TeamRoutine.read(recurring("assignee: a\nrecurring: true\nschedule: {cron: \"0 9 * * *\"}\n", body: "Review {{repo}}."))
            t.expect(asks.errors.first?.contains("cannot run by the clock") == true, "\(asks.errors)")
        },
        // theirs: server/src/__tests__/company-portability.test.ts › company portability › migrates legacy schedule.recurrence imports into routine triggers
        TestCase("company-portability :3092 an older schedule becomes a cron, each kind, and what it cannot say is refused") { t in
            func cron(_ schedule: String) -> String? {
                let r = routines("assignee: a\nschedule: {\(schedule)}\n")
                return r.routines.first?.schedules.first.map { "\($0.cron) \($0.zone)" } ?? r.errors.first
            }
            let start = "timezone: America/Chicago, startsAt: \"2026-03-16T09:00:00-05:00\""
            t.expectEqual(cron("\(start), recurrence: {frequency: weekly, interval: 1, weekdays: [monday]}"), "0 9 * * 1 America/Chicago")
            t.expectEqual(cron("\(start), recurrence: {frequency: weekly}"), "0 9 * * 1 America/Chicago", "its own day")
            t.expectEqual(cron("\(start), recurrence: {frequency: weekly, weekdays: [Friday, monday, friday]}"), "0 9 * * 1,5 America/Chicago")
            t.expectEqual(cron("\(start), recurrence: {frequency: hourly, interval: 2}"), "0 9-23/2 * * * America/Chicago")
            t.expectEqual(cron("recurrence: {frequency: hourly}"), "0 * * * * UTC")
            t.expectEqual(cron("recurrence: {frequency: hourly, interval: 3}"), "0 */3 * * * UTC")
            t.expectEqual(cron("recurrence: {frequency: daily, interval: 2, time: {hour: 7, minute: 30}}"), "30 7 */2 * * UTC")
            t.expectEqual(cron("recurrence: {frequency: monthly, monthDays: [15, 1], months: [6, 1]}"), "0 0 1,15 1,6 * UTC")
            t.expectEqual(cron("\(start), recurrence: {frequency: monthly}"), "0 9 16 * * America/Chicago")
            t.expectEqual(cron("\(start), recurrence: {frequency: yearly}"), "0 9 16 3 * America/Chicago")
            for (bad, why) in [("recurrence: {interval: 1}", "legacy recurrence without frequency"), ("recurrence: {frequency: daily, interval: 0}", "legacy recurrence with an invalid interval"),
                               ("startsAt: nonsense, recurrence: {frequency: daily}", "an invalid legacy startsAt/timezone combination"), ("recurrence: {frequency: daily, time: {hour: 24}}", "legacy recurrence with an invalid time"),
                               ("recurrence: {frequency: daily, weekdays: [monday]}", "unsupported legacy daily recurrence constraints"), ("recurrence: {frequency: weekly, interval: 2}", "legacy weekly recurrence with interval > 1"),
                               ("recurrence: {frequency: weekly}", "legacy weekly recurrence without weekdays"), ("recurrence: {frequency: monthly}", "legacy monthly recurrence without monthDays"),
                               ("recurrence: {frequency: monthly, interval: 2}", "legacy monthly recurrence with interval > 1"), ("recurrence: {frequency: monthly, ordinalWeekdays: [1]}", "legacy ordinal monthly recurrence"),
                               ("recurrence: {frequency: yearly}", "legacy yearly recurrence without month/monthDay anchors"), ("recurrence: {frequency: yearly, interval: 2}", "legacy yearly recurrence with interval > 1"),
                               ("recurrence: {frequency: fortnightly}", "unsupported legacy recurrence frequency \"fortnightly\"")] {
                t.expectEqual(cron(bad), "Recurring task monday-review uses \(why); say its cron in schedule.", bad)
            }
            t.expectEqual(routines("assignee: a\nschedule: {recurrence: {frequency: daily, count: 3}}\n").warnings, ["Recurring task monday-review has an end: its routine has none."])
        },
        // theirs: server/src/__tests__/company-portability.test.ts › company portability › imports recurring tasks without a project or assignee as paused routines
        // theirs: server/src/__tests__/company-portability.test.ts › company portability › pauses imported agents and routines when pauseAutomations is requested
        // theirs: server/src/__tests__/company-portability.test.ts › company portability › leaves imported agents and routines active when pauseAutomations is absent
        TestCase("company-portability :3166 :2951 :3023 with nobody to do it, it is paused and that is said; asked to start paused, all of it is; not asked, none") { t in
            let none = routines("recurring: true\nschedule: {cron: \"0 9 * * 1\"}\n")
            t.expectEqual(none.routines.map(\.paused), [true])
            t.expectEqual(none.warnings, ["Recurring task monday-review has no assignee; the routine will stay paused until one is set."])
            t.expectEqual(plan(template("content-machine"), folder: "content-machine").routines.map(\.paused), [false])
            t.expectEqual(plan(template("content-machine"), folder: "content-machine") { $0.paused = true }.routines.map(\.paused), [true])
            let zoned = plan(template("content-machine"), folder: "content-machine") { $0.zone = "Europe/Rome" }
            t.expectEqual(zoned.routines.first?.schedules.first?.zone, "Europe/Rome")
            t.expectEqual(plan(template("content-machine"), folder: "content-machine") { $0.zone = "Nowhere/City" }.errors, ["Nowhere/City is not a time zone"])
        },
    ])
}
