import Foundation
@testable import LampBoardCore
import TestKit

/// What a team needs and what it takes with it (F14, F22, F28), and the standing chat (O08).
enum TeamTravelSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func why(_ body: () throws -> Void) -> String? {
        do { try body(); return nil } catch { return "\(error)" }
    }
    static func agent(_ head: [String]) -> String { "---\n\((["name: L"] + head).joined(separator: "\n"))\n---\n\nWork.\n" }
    static let needy = ["TEAM.md": "---\nname: T\n---\n", "agents/lead/AGENTS.md": agent(["inputs:", "  env:", "    BOT_TOKEN: {kind: secret, requirement: required}",
        "    REGION: {kind: plain, default: eu}", "    NOTE: {kind: plain}"])]
    static func inputs(_ f: [String: String]) -> [EnvInput] { TeamNeeds.inputs(f).inputs }

    static let suite = TestSuite("Team travel", [

        // MARK: company-portability.test.ts and teams-catalog-service.test.ts (Paperclip, MIT): inputs

        TestCase("company-portability :1874 :2423 reads env inputs back, of a role and of a project, each once") { t in
            let files = ["agents/lead/AGENTS.md": agent(["inputs: {env: {A_TOKEN: {requirement: required}}}"]),
                         "projects/p/PROJECT.md": "---\nname: P\nslug: shop\ninputs: {env: {PORT: {kind: plain, default: 80}}}\n---\n", "projects/p/tasks/t/TASK.md": agent(["inputs: {env: {X: {}}}"])]
            t.expectEqual(inputs(files), [EnvInput(key: "A_TOKEN", role: "lead", project: nil, kind: .secret, required: true, defaultValue: nil),
                                          EnvInput(key: "PORT", role: nil, project: "shop", kind: .plain, required: false, defaultValue: "80")])
        },
        TestCase("company-portability :1924 and teams-catalog-service :428 what the person gives is set, the rest has its default") { t in
            t.expectEqual(try? TeamNeeds.filling(["BOT_TOKEN": "abc"], inputs: inputs(needy), env: ""), ["BOT_TOKEN": "abc", "REGION": "eu"])
            t.expectEqual(try? TeamNeeds.filling([:], inputs: inputs(needy), env: "BOT_TOKEN=x\nREGION=us\n"), [:])
            let needs = TeamNeeds.of(needy, env: "REGION='us'\nBOT_TOKEN=\n")
            t.expectEqual(needs.missing, ["BOT_TOKEN"])
            t.expectEqual(needs.needs.map { "\($0.input.key) \($0.isSet)" }, ["BOT_TOKEN false", "NOTE false", "REGION true"])
        },
        TestCase("company-portability :2115 :5713 one wrong and none is set") { t in
            t.expectEqual(why { _ = try TeamNeeds.filling(["BOT_TOKEN": "abc", "OTHER": "x"], inputs: inputs(needy), env: "") }, "OTHER is not an input of this team")
            t.expectEqual(why { _ = try TeamNeeds.filling(["BOT_TOKEN": " "], inputs: inputs(needy), env: "") }, "BOT_TOKEN is empty")
            t.expectEqual(why { _ = try TeamNeeds.filling(["REGION": "us"], inputs: inputs(needy), env: "") }, "required and not given: BOT_TOKEN")
            t.expectEqual(why { _ = try TeamNeeds.filling(["BOT_TOKEN": "a\0b"], inputs: inputs(needy), env: "") }, "BOT_TOKEN is not a text")
        },
        TestCase(".env: no byte there is written again, what is new goes at its end, a name with a value is the person's (verifier three, F22)") { t in
            func added(_ values: [String: String], _ text: String) -> String { do { return try DotEnv.addition(values, to: text) } catch { return "\(error)" } }
            t.expectEqual(added(["BOT_TOKEN": "a b", "NEW": "x$y"], "# mine\n\nOTHER = keep me\nBOT_TOKEN="), "\nBOT_TOKEN='a b'\nNEW='x$y'\n")
            t.expectEqual(added(["A": "it's \"$x\" `y`\n\\"], ""), "A=\"it's \\\"\\$x\\\" \\`y\\`\\n\\\\\"\n")
            t.expectEqual(added(["A": "plain-1.2"], "\n"), "A=plain-1.2\n")
            t.expectEqual(added([:], "A=1"), "")
            // A value there is left.
            let there = " has a value in .env: it is changed there, by you"
            for text in ["A=1", "export A=1\n", "A=\nA=1\n", "A=1\r\nB=2\r\n", "\u{FEFF}A=1\n", "B='x\ny'\nA=1\n", "A='never closed\nB=1\n"] { t.expectEqual(added(["A": "2"], text), "A" + there, text.debugDescription) }
            t.expectEqual(added(["A": "2", "B": "2", "C": "2"], "B=1\nA=1\n"), "A, B" + there)
            t.expectEqual(added(["C": "2"], "A='never closed\nB=1\n"), "a quote in .env never closes: nothing is added after it")
            // Windows line ends: every line is a line, and the new one ends as they do.
            t.expectEqual(added(["NEW": "9"], "AAA=1\r\nBBB=2"), "\r\nNEW=9\r\n")
            t.expectEqual(added(["NEW": "9"], "AAA=1\r\nBBB=2\r\n"), "NEW=9\r\n")
            t.expectEqual(DotEnv.names("AAA=1\r\nBBB=\r\nCCC=2\r\n"), ["AAA", "CCC"])
            // A value over lines is one value: a name inside it is nobody's.
            for quote in ["'", "\"", "`"] {
                let key = "KEYFILE=\(quote)-----BEGIN\nAAA=inside\n-----END\(quote) # mine\n"
                t.expectEqual(added(["AAA": "9"], key), "AAA=9\n", quote)
                t.expectEqual(DotEnv.names(key + "BBB=1\n"), ["KEYFILE", "BBB"], quote)
            }
            t.expectEqual(added(["B": "2"], "A=\"one \\\" two\nB=in\"\n"), "B=2\n", "an escaped quote does not close")
            t.expectEqual(DotEnv.names("A=1\nB=\nC=\"\"\nD=''\n#E=1\nexport F=2\n G = 3\n1H=4\nno line"), ["A", "F", "G"])
        },
        TestCase("company-portability :3375 sensitive names with a separator and without; a monkey is none") { t in
            for yes in ["APIKEY", "GITHUBAUTH", "PRIVATEKEY", "OPENAI_KEY", "OPENAI_API_KEY", "MY-KEY", "KEY", "TOKEN", "BOT_TOKEN", "DB_PASSWORD", "dbPasswd", "SESSION_COOKIE", "JWT",
                        "CONNECTIONSTRING", "ACCESS_TOKEN", "BEARER_X", "CLIENT_SECRET", "AWS_CREDENTIALS"] { t.expect(SecretName.matches(yes), yes) }
            for yes in ["GITHUB_PAT", "DB_PASSPHRASE", "DATABASE_URL", "REDIS_URI", "SENTRY_DSN", "API_TOKENS", "AUTHORIZATION", "githubPat", "SLACK_WEBHOOK_URL", "SSH_KEY"] { t.expect(SecretName.matches(yes), yes) }
            for no in ["MAX_TOKENS", "TOKENIZER", "TOKENIZER_PATH", "COOKIE_DOMAIN", "AUTHOR_NAME", "CONTEXT_TOKENS", "PATH", "PATTERN", "BASE_URL"] { t.expect(!SecretName.matches(no), no) }
            for no in ["MONKEY", "NODE_ENV", "PORT", "REGION", "KEYBOARD", "HOCKEY_TEAM"] { t.expect(!SecretName.matches(no), no) }
        },

        // MARK: company-portability.test.ts and portability-fidelity.test.ts: export

        TestCase("company-portability :789 :2368 a value in a header travels as a declaration, a secret's with no value") { t in
            let files = ["TEAM.md": "---\nname: T\ndescription: d\n---\n", ".lampboard.yaml": "mode: flat\naccount: mine-99\nroles:\n  lead:\n    tokens: 5\n",
                         "agents/lead/AGENTS.md": agent(["env:", "  OPENAI_API_KEY: sk-inline-secret-value", "  OPENAI_KEY: {type: plain, value: sk-short-key}", "  MONKEY: {type: plain, value: banana}",
                                                         "  NODE_ENV: {type: plain, value: development}"]),
                         "projects/p/PROJECT.md": "---\nname: P\nenv: {DB_PASSWORD: hunter2}\n---\n\nText.\n"]
            let made = TeamExport.make(files, name: "T")
            let all = made.files.values.joined()
            for secret in ["sk-inline", "sk-short", "hunter2", "mine-99"] { t.expect(!all.contains(secret), secret) }
            t.expectEqual(inputs(made.files).map { "\($0.key) \($0.kind.rawValue) \($0.defaultValue ?? "-")" },
                          ["MONKEY plain banana", "NODE_ENV plain development", "OPENAI_API_KEY secret -", "OPENAI_KEY secret -", "DB_PASSWORD secret -"])
            t.expectEqual(made.warnings, ["3 values are not included in the export.", "plain values go with it as defaults: MONKEY, NODE_ENV."])
            t.expectEqual(Frontmatter.yaml(made.files[".lampboard.yaml"] ?? "")["roles"], .map(["lead": .map(["tokens": .number(5)])]))
            t.expect(made.files["README.md"]!.contains("- `OPENAI_KEY`: secret, optional"), made.files["README.md"]!)
            t.expect(made.files["projects/p/PROJECT.md"]!.hasSuffix("Text.\n"), "the text stays")
        },
        TestCase("a value that is a key by its look does not travel, whatever its name; what goes is said") { t in
            let files = ["TEAM.md": "---\nname: T\ndescription: d\n---\n", ".lampboard.yaml": "mode: flat\naccount: default\n",
                         "agents/lead/AGENTS.md": agent(["env:", "  GITHUB_PAT: ghp_" + "secret123", "  DATABASE_URL: \"postgres://u:pw@h/d\"", "  STRIPE: sk_live_" + "1234567", "  API_KEY: zzz", "  REGION: eu",
                                                         "inputs:", "  env:", "    ODD: {kind: plain, default: xoxb-" + "12345678}"]),
                         "agents/lead/NOTES.md": "The token is ghp_" + "abcdefgh1\n"]
            let made = TeamExport.make(files, name: "T")
            let head = made.files["agents/lead/AGENTS.md"] ?? ""
            for value in ["secret123", "pw@h", "1234567", "zzz"] { t.expect(!head.contains(value), value) }
            t.expectEqual(made.warnings, ["5 values are not included in the export.",
                                          "agents/lead/NOTES.md has what looks like a key in it, and goes as it is: look at it.", "plain values go with it as defaults: REGION."])
            t.expect(TeamNeeds.inputs(files).problems.contains { $0.contains("ODD") }, "said by the check too")
            t.expect(!SecretName.isShown(in: "https://example.com/a?b=c plain words, sk and eyJ"), "words are words")
        },
        TestCase("every template exported is a team again, and says nobody's account") { t in
            for template in TeamCatalog.templates {
                let made = TeamExport.make(template.files, name: template.name)
                let check = TeamFormat.check(files: made.files, folder: template.slug, skills: CarriedSkills.slugs)
                t.expect(check.isValid, "\(template.slug): \(check.problems)")
                var was = template.team
                was?.account = "default"
                // What a team from outside may not ask is left out, and said (F24): it comes back in as the person's default.
                let fresh = RoleSettings()
                for i in was?.roles.indices ?? 0..<0 {
                    if was?.roles[i].settings.permissions == .skip { was?.roles[i].settings.permissions = fresh.permissions }
                    if was?.roles[i].settings.agent == .command { was?.roles[i].settings.agent = fresh.agent }
                }
                t.expectEqual(check.team, was, template.slug)
                let left = template.team?.roles.filter { $0.settings.permissions == .skip }.map(\.slug) ?? []
                for slug in left { t.expect(made.warnings.contains { $0.hasPrefix("\(slug) skips permissions here: left out") }, "\(template.slug): \(slug) said") }
            }
        },
        TestCase("company-portability :5978 handles circular reportsTo chains without infinite recursion during export") { t in
            let made = TeamExport.make(["TEAM.md": "---\nname: T\n---\n", "agents/agent-a/AGENTS.md": agent(["reportsTo: agent-b"]), "agents/agent-b/AGENTS.md": agent(["reportsTo: agent-a"]),
                                        "agents/self/AGENTS.md": agent(["reportsTo: self"])], name: "T")
            for slug in ["agent-a", "agent-b", "self"] { t.expectEqual(made.files["README.md"]!.components(separatedBy: "(`\(slug)`)").count, 2, slug) }
        },
        TestCase("portability-fidelity :22 :26 :39 no warning when all goes with it; one for each thing left, counted") { t in
            t.expectEqual(TeamExport.Left().warnings, [])
            t.expectEqual(TeamExport.make(TeamCatalog.templates[0].files, name: "x").warnings, [])
            t.expectEqual(TeamExport.Left(values: 5, keptSkills: 1, answers: 7).warnings, [
                "5 values are not included in the export.", "1 kept skill is not included in the export.", "7 answers are not included in the export."])
        },
        TestCase("portability-fidelity :58 :63 :71 counts go round; what is none is refused") { t in
            let left = TeamExport.Left(values: 0, keptSkills: 12, answers: 3)
            t.expectEqual((try? JSONEncoder().encode(left)).flatMap { TeamExport.Left($0) }, left)
            for bad in ["null", "[]", "\"counts\"", "{\"values\":1,\"keptSkills\":2}", "{\"values\":-1,\"keptSkills\":0,\"answers\":0}", "{\"values\":1e999,\"keptSkills\":0,\"answers\":0}",
                        "{\"values\":1.5,\"keptSkills\":0,\"answers\":0}", "{\"values\":\"1\",\"keptSkills\":0,\"answers\":0}"] { t.expectNil(TeamExport.Left(Data(bad.utf8)), bad) }
        },

        // MARK: the sidecar (F14)

        TestCase("teams-catalog-service :172 keeps what the package declares while adding where it came from") { t in
            let origin = CatalogOrigin(id: "lampboard:bundled:x:t", key: "lampboard/bundled/x/t", hash: "sha256:1")
            for template in TeamCatalog.templates {
                guard var team = template.team else { return t.fail(template.slug) }
                team.origin = origin
                let files = TeamWriter.files(team)
                let back = TeamFormat.check(files: files, folder: template.slug)
                t.expectEqual(back.problems, [], template.slug)
                t.expectEqual(back.team?.origin, origin)
                t.expectEqual(back.team?.roles.map(\.settings), team.roles.map(\.settings))
                t.expect(files[".lampboard.yaml"]!.contains("origin:"), "written")
                // Read, changed and written again, it is still there.
                var draft = back.team!
                draft.budget = 5
                t.expectEqual(TeamFormat.check(files: TeamWriter.files(draft), folder: template.slug).team?.origin, origin)
            }
            var f = TeamsSuite.minimal(extra: "origin: {key: x}\n")
            t.expectEqual(TeamsSuite.said(TeamsSuite.check(f)), [".lampboard.yaml: origin needs the id of what it came from"])
            f = TeamsSuite.minimal(extra: "origin: {id: a}\n")
            t.expectEqual(TeamsSuite.check(f).team?.origin, CatalogOrigin(id: "a"))
        },

        // MARK: onboarding-chat-route.test.ts

        TestCase("onboarding-chat-route :35 :55 one chat for a person and an agent, with the beginning as background") { t in
            let seed = StandingChat.Seed(organization: "Shop", goals: ["Launch a robotics newsletter"], initialIdea: "Draft an editorial plan", initialDetails: "One page")
            let first = StandingChat.open([], project: "shop", role: "ceo", seed: seed, id: "1", at: t0)
            let again = StandingChat.open(first.chats, project: "shop", role: "ceo", seed: .init(), id: "2", at: t0)
            t.expectEqual(again.chat, first.chat)
            t.expectEqual(again.chats.count, 1)
            t.expectEqual(StandingChat.open(again.chats, project: "shop", role: "engineer", seed: .init(), id: "3", at: t0).chats.count, 2)
            let prompt = first.chat.prompt
            for said in ["- Organization: Shop", "- Goal: Launch a robotics newsletter", "- Initial idea: Draft an editorial plan", "- Details: One page", "start nothing until the person accepts it",
                         "background, not as authorization"] { t.expect(prompt.contains(said), said) }
            t.expect(StandingChat.open([], project: "p", role: "r", seed: .init(), id: "1", at: t0).chat.prompt.hasSuffix("Background:\n- none was given"), "nothing invented")
        },
    ])
}
