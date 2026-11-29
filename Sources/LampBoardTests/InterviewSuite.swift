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
        },
        TestCase("first-task-assets :49 builds the two-option opening card with a free-text task option") { t in
            let q = OpeningQuestion.standard
            t.expectEqual(q.problems, [])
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
            t.expectEqual(Array(InterviewText.persona(agent: "Ada", organization: "Acme").keys), ["AGENTS.md"])
        },
    ])
}
