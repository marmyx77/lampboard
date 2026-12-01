import Foundation
import LampBoardCore
import TestKit

/// The interview before any model is called (O01, O02, O10).
enum InterviewSuite {

    static func card(_ change: (inout OpeningQuestion) -> Void) -> [String] {
        var q = OpeningQuestion.standard
        change(&q)
        return OpeningQuestion.read((try? JSONEncoder().encode(q)) ?? Data()).problems
    }

    static let suite = TestSuite("Interview", [

        // MARK: server/src/services/onboarding-first-task-assets.test.ts (Paperclip, MIT)

        TestCase("first-task-assets :18 fills the name and organization when present") { t in
            t.expectEqual(InterviewText.filled("I'm {{agentName}}, chief of staff for {{organizationName}}.", agent: " Ada ", organization: "Acme"),
                          "I'm Ada, chief of staff for Acme.")
        },
        TestCase("first-task-assets :26 drops the name and its trailing separator when no name is set") { t in
            for none in [nil, "", "  "] {
                t.expectEqual(InterviewText.filled("I'm {{agentName}}, your first agent teammate.", agent: none, organization: nil),
                              "I'm your first agent teammate.")
            }
        },
        TestCase("first-task-assets :33 falls back to a generic organization label when missing") { t in
            for none in [nil, "", "  "] {
                t.expectEqual(InterviewText.filled("for {{organizationName}}.", agent: nil, organization: none), "for your organization.")
            }
        },
        TestCase("first-task-assets :40 renders the greeting with the agent name") { t in
            let greeting = InterviewText.greeting(agent: "Ada")
            t.expect(greeting.contains("Welcome to LampBoard! I'm Ada, your first agent teammate."), greeting)
            t.expect(!greeting.contains("What would you like to do?"), "the question is the card's")
            t.expect(!greeting.contains("{{"), greeting)
            // The row's «name dropped cleanly», on the greeting itself.
            for none in [nil, "", " "] {
                t.expectEqual(InterviewText.greeting(agent: none),
                              "Welcome to LampBoard! I'm your first agent teammate. Pick how you'd like to start and I'll take it from there.")
            }
            t.expectEqual(InterviewText.filled("{{agentName}} here, with {{organizationName}}", agent: nil, organization: " Acme "), "here, with Acme")
            t.expectEqual(InterviewText.filled("{{agentName}}\u{301} {{organizationName}}\u{301}", agent: "Ada", organization: "Acme"), "Ada\u{301} Acme\u{301}")
        },
        TestCase("first-task-assets :49 builds the two-option opening card with a free-text task option") { t in
            let q = OpeningQuestion.standard
            t.expectEqual(q.problems, [])
            // Theirs is `id`, single and required: ours is the item's identity, one choice of two, and no answer without one.
            t.expectEqual(OpeningQuestion.identity, "first-task-opening")
            t.expectEqual(q.options.count, 2)
            t.expectNil(OpeningQuestion.choice(option: nil, text: nil))
            t.expectEqual(q.options[0].description, "A few questions about what you're building, then a short plan and the team to carry it out, for you to approve.")
            t.expectEqual(q.options[1].description, "Describe it and I'll propose how to get it done.")
            t.expectEqual(q.submitLabel, "Continue")
            t.expectEqual(q.prompt, "What would you like to do?")
            t.expectEqual(q.options.map(\.id), ["interview", "task"])
            t.expectEqual(q.options[0].label, "Interview me and propose a plan and an agent team to execute it.")
            t.expectNil(q.options[0].freeText)
            t.expectEqual(q.options[1].label, "I have a task in mind")
            t.expectEqual(q.options[1].freeText, true)
        },
        TestCase("first-task-assets.ts: the loader refuses a broken card, every problem at once") { t in
            t.expectEqual(card { $0.options[0].id = "talk" }, ["an option must keep the id \"interview\""])
            t.expectEqual(card { $0.options[1].id = "do" }, ["an option must keep the id \"task\""])
            t.expectEqual(card { $0.options[1].freeText = nil }, ["the \"task\" option must take the person's own words (freeText)"])
            t.expectEqual(card { $0.prompt = " "; $0.options.removeFirst() },
                          ["the question needs its words", "the question has two options, not 1", "an option must keep the id \"interview\""])
            t.expectEqual(OpeningQuestion.read(Data("{}".utf8)).problems, ["is not a question with a prompt and its options"])
            t.expectEqual(card { _ in }, [])
            t.expectEqual(card { $0.options[0].label = " " }, ["the option \"interview\" needs its words"])
            t.expectEqual(card { $0.options[1].id = "interview" }, ["two options have the same id", "an option must keep the id \"task\""])
            t.expectEqual(card { $0.prompt = String(repeating: "x", count: 4001) }, ["the question is longer than 4000 characters"])
            t.expectEqual(card { $0.helpText = String(repeating: "x", count: 4001) }, ["the question is longer than 4000 characters"])
            t.expectEqual(card { $0.submitLabel = String(repeating: "x", count: 121) }, ["the button is longer than 120 characters"])
            var q = OpeningQuestion.standard
            q.prompt = " What? "
            q.helpText = "Help"
            let read = OpeningQuestion.read((try? JSONEncoder().encode(q)) ?? Data()).question
            t.expectEqual(read?.prompt, "What?")
            t.expectEqual(read?.helpText, "Help")
        },
        TestCase("the task option takes words; words alone are a task; none is no answer yet") { t in
            t.expectEqual(OpeningQuestion.choice(option: "interview", text: nil), .interview)
            t.expectEqual(OpeningQuestion.choice(option: "task", text: " fix the shop "), .task("fix the shop"))
            t.expectEqual(OpeningQuestion.choice(option: nil, text: "fix the shop"), .task("fix the shop"))
            t.expectNil(OpeningQuestion.choice(option: "task", text: " "))
            t.expectNil(OpeningQuestion.choice(option: nil, text: nil))
            t.expectNil(OpeningQuestion.choice(option: "other", text: "x"))
        },
        TestCase("first-task-assets :164 renders the persona with placeholders filled") { t in
            let persona = InterviewText.persona(agent: "Ada", organization: "Acme")["AGENTS.md"] ?? ""
            t.expect(persona.contains("You are Ada, chief of staff for Acme."), persona)
            t.expect(!persona.contains("{{"), persona)
        },
        TestCase("first-task-assets :174 returns an AGENTS.md-keyed bundle for the first agent") { t in
            t.expectEqual(InterviewText.persona(agent: "Ada", organization: "Acme"), ["AGENTS.md": """
            You are Ada, chief of staff for Acme. You are the person's main point of contact for carrying out requests and coordinating the project's work.

            Speak to the person in plain language: say what happened, what it means for them, and what comes next. Never narrate internal mechanics (receipts, policies, runs, commands) or show raw ids; name an item by its title.
            """])
        },
        TestCase("T-O02 T-O10 the Mac's first conversation: the greeting without its «pick» when the person picked already; the new project's chief is the persona") { t in
            t.expectEqual(InterviewText.greeting(agent: nil, project: "bakery", picked: true), "Welcome to LampBoard! I'm your first agent teammate for bakery.")
            t.expectEqual(InterviewText.greeting(agent: "Ada", project: "bakery", picked: true), "Welcome to LampBoard! I'm Ada, your first agent teammate for bakery.")
            t.expectEqual(InterviewText.greeting(agent: "Ada", project: "bakery", picked: false), InterviewText.greeting(agent: "Ada"))
            let chief = TeamDraft.chief(name: "bakery")
            t.expectEqual(chief.roles.map { "\($0.slug) \($0.name)" }, ["chief Chief of staff"])
            t.expect(chief.roles.first?.instructions.hasPrefix("You are chief of staff for bakery. You are the person's main point of contact") == true, chief.roles.first?.instructions ?? "")
            t.expectEqual(chief.problems, [])
            let files = chief.files(slug: "bakery")
            t.expect(files["agents/chief/AGENTS.md"]?.contains("You are chief of staff for bakery.") == true, files.keys.sorted().joined(separator: ","))
            t.expect(TeamFormat.check(files: files, folder: "bakery").isValid, "a team that checks")
            // T-O10: the chief's HEARTBEAT, SOUL and TOOLS beside its persona, in our words.
            for name in ["HEARTBEAT.md", "SOUL.md", "TOOLS.md"] {
                let text = files["agents/chief/" + name] ?? ""
                t.expect(!text.isEmpty, name)
                t.expect(!text.lowercased().contains("paperclip") && !text.contains("/api/") && !text.contains("$AGENT_HOME"), name)
            }
            t.expect(files["agents/chief/HEARTBEAT.md"]?.contains("lampd work show --project") == true, "its checklist on lampd's verbs")
            t.expect(files["agents/chief/SOUL.md"]?.contains("Default to action.") == true, "the soul as it ships")
            t.expect(files["agents/chief/AGENTS.md"]?.contains("run the checklist in HEARTBEAT.md") == true, "the persona points to them")
        },
        TestCase("T-O15 the wizard: the first agent's role fills its name unless the person wrote one, and the team is that agent's") { t in
            t.expectEqual(FirstTaskBrief.roles.first?.key, "chief")
            t.expectEqual(FirstTaskBrief.agentName("Chief of staff", role: "cto"), "CTO")
            t.expectEqual(FirstTaskBrief.agentName("CTO", role: "engineer"), "Engineer", "a role's name is no one's own")
            t.expectEqual(FirstTaskBrief.agentName("Ada", role: "cto"), "Ada", "the person's word stays")
            t.expectEqual(FirstTaskBrief.agentName("CTO", role: "chief"), "Chief of staff")
            t.expectEqual(FirstTaskBrief.agentName("Ada", role: "chief"), "Ada")
            let team = TeamDraft.chief(name: "bakery", agent: "CTO")
            t.expectEqual(team.roles.map { "\($0.slug) \($0.name)" }, ["cto CTO"])
            t.expect(team.roles.first?.instructions.hasPrefix("You are CTO, chief of staff for bakery.") == true, team.roles.first?.instructions ?? "")
            t.expect(team.files(slug: "bakery")["agents/cto/HEARTBEAT.md"] != nil, "its files under its own slug")
            t.expect(TeamFormat.check(files: team.files(slug: "bakery"), folder: "bakery").isValid, "a team that checks")
        },
    ])
}
